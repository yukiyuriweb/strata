import Foundation
import simd

/// Vertex layout shared directly with the Metal isometric shader (64-byte stride).
public struct VoxelVertex: Sendable {
    public var position: SIMD3<Float>
    public var color: SIMD4<Float>
    /// (topR, topG, topB, styleFlag: 0 = regular, 1 = grass-cap side, 2 = water)
    public var topTintAndFlag: SIMD4<Float>
    /// Local face UV in [0, 1] for grass-cap stripe and subtle block edge bevel
    public var faceUV: SIMD2<Float>
    /// Per-vertex ambient occlusion brightness multiplier [0.58 ... 1.0]
    public var ao: Float
    public var pad: Float

    public init(
        position: SIMD3<Float>,
        color: SIMD4<Float>,
        topTintAndFlag: SIMD4<Float>,
        faceUV: SIMD2<Float>,
        ao: Float
    ) {
        self.position = position
        self.color = color
        self.topTintAndFlag = topTintAndFlag
        self.faceUV = faceUV
        self.ao = ao
        self.pad = 0
    }
}

public struct ChunkMeshData: Sendable {
    public let coord: ChunkCoord
    public let opaqueVertices: [VoxelVertex]
    public let waterVertices: [VoxelVertex]
    public let isExplored: Bool

    public var isEmpty: Bool {
        opaqueVertices.isEmpty && waterVertices.isEmpty
    }
}

public struct VoxelMeshData: Sendable {
    public let opaqueVertices: [VoxelVertex]
    public let waterVertices: [VoxelVertex]
    public let originChunkX: Int
    public let originChunkZ: Int
    public let chunkCount: Int

    public static let empty = VoxelMeshData(
        opaqueVertices: [],
        waterVertices: [],
        originChunkX: 0,
        originChunkZ: 0,
        chunkCount: 0
    )
}

/// Builds culled, AO-shaded 3D voxel meshes per chunk from real `.pump` chunks (with predicted-terrain fallback).
public enum VoxelMeshBuilder {
    private static let aoCurve: [Float] = [1.0, 0.85, 0.72, 0.58]

    /// Convenience helper used by tests to build a combined mesh around `(cameraX, cameraZ)`.
    public static func buildMesh(
        regionDirectory: URL?,
        cameraX: Double,
        cameraZ: Double,
        maxY: Int,
        dimension: Dimension,
        seed: Int64?,
        chunkRadius: Int = 4
    ) -> VoxelMeshData {
        let centerCX = Int(floor(cameraX / 16.0))
        let centerCZ = Int(floor(cameraZ / 16.0))
        var coords: [ChunkCoord] = []
        for dz in -chunkRadius...chunkRadius {
            for dx in -chunkRadius...chunkRadius {
                coords.append(ChunkCoord(cx: centerCX + dx, cz: centerCZ + dz))
            }
        }
        let meshes = buildChunkMeshes(
            coords: coords,
            regionDirectory: regionDirectory,
            maxY: maxY,
            dimension: dimension,
            seed: seed
        )
        var opaque: [VoxelVertex] = []
        var water: [VoxelVertex] = []
        var exploredCount = 0
        for mesh in meshes.values {
            opaque.append(contentsOf: mesh.opaqueVertices)
            water.append(contentsOf: mesh.waterVertices)
            if mesh.isExplored { exploredCount += 1 }
        }
        return VoxelMeshData(
            opaqueVertices: opaque,
            waterVertices: water,
            originChunkX: centerCX,
            originChunkZ: centerCZ,
            chunkCount: exploredCount
        )
    }

    /// Loads and meshes only the requested `coords`, reading `.pump` files grouped by region.
    public static func buildChunkMeshes(
        coords: [ChunkCoord],
        regionDirectory: URL?,
        maxY: Int,
        dimension: Dimension,
        seed: Int64?
    ) -> [ChunkCoord: ChunkMeshData] {
        guard !coords.isEmpty else { return [:] }

        var loadedChunks: [ChunkCoord: VoxelChunk] = [:]
        if let regionDirectory {
            loadedChunks = PumpParser.loadSpecificVoxelChunks(
                regionDirectory: regionDirectory,
                coords: coords
            )
        }

        let biomeGen = seed.map { SeedBiomeGenerator(seed: $0) }
        var results: [ChunkCoord: ChunkMeshData] = [:]
        results.reserveCapacity(coords.count)

        for coord in coords {
            if let chunk = loadedChunks[coord] {
                results[coord] = meshSingleChunk(
                    coord: coord,
                    chunk: chunk,
                    neighborChunks: loadedChunks,
                    maxY: maxY
                )
            } else if let biomeGen {
                results[coord] = meshPredictedChunk(
                    coord: coord,
                    gen: biomeGen,
                    dimension: dimension,
                    maxY: maxY
                )
            }
        }

        return results
    }

    private static func meshSingleChunk(
        coord: ChunkCoord,
        chunk: VoxelChunk,
        neighborChunks: [ChunkCoord: VoxelChunk],
        maxY: Int
    ) -> ChunkMeshData {
        var opaque: [VoxelVertex] = []
        var water: [VoxelVertex] = []
        opaque.reserveCapacity(4200)
        water.reserveCapacity(512)

        let baseWX = coord.cx * 16
        let baseWZ = coord.cz * 16

        @inline(__always)
        func blockState(wx: Int, wy: Int, wz: Int) -> UInt16 {
            if wy > maxY { return 0 }
            let lx = wx - baseWX
            let lz = wz - baseWZ
            if lx >= 0 && lx < 16 && lz >= 0 && lz < 16 {
                return chunk.stateID(lx: lx, worldY: wy, lz: lz)
            }
            let cx = wx >= 0 ? (wx >> 4) : ((wx + 1) / 16 - 1)
            let cz = wz >= 0 ? (wz >> 4) : ((wz + 1) / 16 - 1)
            guard let neighbor = neighborChunks[ChunkCoord(cx: cx, cz: cz)] else { return 0 }
            return neighbor.stateID(lx: wx & 15, worldY: wy, lz: wz & 15)
        }

        @inline(__always)
        func isOpaqueBlock(wx: Int, wy: Int, wz: Int) -> Bool {
            let sid = blockState(wx: wx, wy: wy, wz: wz)
            if sid == 0 || sid == 26809 || sid == 26810 { return false }
            let kind = BlockPalette.appearance(forStateID: sid).kind
            return kind == .solid || kind == .leaves
        }

        @inline(__always)
        func vertexAO(_ s1: Bool, _ s2: Bool, _ corner: Bool) -> Float {
            if s1 && s2 { return aoCurve[3] }
            let count = (s1 ? 1 : 0) + (s2 ? 1 : 0) + (corner ? 1 : 0)
            return aoCurve[count]
        }

        for sIdx in 0..<chunk.sectionCount {
            let sec = chunk.sections[sIdx]
            if sec.isEmpty { continue }
            let baseY = chunk.minY + sIdx * 16
            if baseY > maxY { continue }
            let topLY = min(15, maxY - baseY)

            for ly in 0...topLY {
                let wy = baseY + ly
                let yOff = ly << 8
                for lz in 0..<16 {
                    let wz = baseWZ + lz
                    let zOff = yOff | (lz << 4)
                    for lx in 0..<16 {
                        let sid = sec[zOff | lx]
                        if sid == 0 || sid == 26809 || sid == 26810 { continue }

                        let app = BlockPalette.appearance(forStateID: sid)
                        guard app.isVisibleSurface else { continue }
                        let wx = baseWX + lx

                        let isWater = app.kind == .water
                        let jitter = blockJitter(wx: wx, wy: wy, wz: wz)
                        let topRGB = SIMD3<Float>(
                            Float(app.r) / 255.0 * jitter,
                            Float(app.g) / 255.0 * jitter,
                            Float(app.b) / 255.0 * jitter
                        )
                        let sideRGB = SIMD3<Float>(
                            Float(app.sideR) / 255.0 * jitter,
                            Float(app.sideG) / 255.0 * jitter,
                            Float(app.sideB) / 255.0 * jitter
                        )
                        let fx = Float(wx)
                        let fy = Float(wy)
                        let fz = Float(wz)
                        let topY = isWater ? (fy + 0.88) : (fy + 1.0)
                        let alpha: Float = isWater ? 0.68 : 1.0
                        let sideFlag: Float = app.hasGrassCap ? 1.0 : (isWater ? 2.0 : 0.0)

                        // +Y top face
                        let upState = blockState(wx: wx, wy: wy + 1, wz: wz)
                        let showTop = isWater ? (upState == 0 || upState == 26809 || upState == 26810) : !isOpaqueState(upState)
                        if showTop {
                            let ao00 = isWater ? 1.0 : vertexAO(
                                isOpaqueBlock(wx: wx - 1, wy: wy + 1, wz: wz),
                                isOpaqueBlock(wx: wx, wy: wy + 1, wz: wz - 1),
                                isOpaqueBlock(wx: wx - 1, wy: wy + 1, wz: wz - 1)
                            )
                            let ao10 = isWater ? 1.0 : vertexAO(
                                isOpaqueBlock(wx: wx + 1, wy: wy + 1, wz: wz),
                                isOpaqueBlock(wx: wx, wy: wy + 1, wz: wz - 1),
                                isOpaqueBlock(wx: wx + 1, wy: wy + 1, wz: wz - 1)
                            )
                            let ao11 = isWater ? 1.0 : vertexAO(
                                isOpaqueBlock(wx: wx + 1, wy: wy + 1, wz: wz),
                                isOpaqueBlock(wx: wx, wy: wy + 1, wz: wz + 1),
                                isOpaqueBlock(wx: wx + 1, wy: wy + 1, wz: wz + 1)
                            )
                            let ao01 = isWater ? 1.0 : vertexAO(
                                isOpaqueBlock(wx: wx - 1, wy: wy + 1, wz: wz),
                                isOpaqueBlock(wx: wx, wy: wy + 1, wz: wz + 1),
                                isOpaqueBlock(wx: wx - 1, wy: wy + 1, wz: wz + 1)
                            )
                            appendQuad(
                                opaque: &opaque, water: &water, isWater: isWater,
                                p0: SIMD3<Float>(fx, topY, fz),
                                p1: SIMD3<Float>(fx, topY, fz + 1),
                                p2: SIMD3<Float>(fx + 1, topY, fz + 1),
                                p3: SIMD3<Float>(fx + 1, topY, fz),
                                ao0: ao00, ao1: ao01, ao2: ao11, ao3: ao10,
                                color: SIMD4<Float>(topRGB, alpha),
                                extra: SIMD4<Float>(topRGB, isWater ? 2.0 : 0.0)
                            )
                        }

                        // +X face (east, 82%)
                        let pxState = blockState(wx: wx + 1, wy: wy, wz: wz)
                        if isWater ? (pxState == 0 || pxState == 26809 || pxState == 26810) : !isOpaqueState(pxState) {
                            let aoB0: Float = isWater ? 1.0 : (isOpaqueBlock(wx: wx + 1, wy: wy - 1, wz: wz) ? 0.78 : 1.0)
                            appendQuad(
                                opaque: &opaque, water: &water, isWater: isWater,
                                p0: SIMD3<Float>(fx + 1, fy, fz),
                                p1: SIMD3<Float>(fx + 1, topY, fz),
                                p2: SIMD3<Float>(fx + 1, topY, fz + 1),
                                p3: SIMD3<Float>(fx + 1, fy, fz + 1),
                                ao0: aoB0, ao1: 1.0, ao2: 1.0, ao3: aoB0,
                                color: SIMD4<Float>(sideRGB * 0.82, alpha),
                                extra: SIMD4<Float>(topRGB * 0.82, sideFlag)
                            )
                        }

                        // -X face (west, 68%)
                        let nxState = blockState(wx: wx - 1, wy: wy, wz: wz)
                        if isWater ? (nxState == 0 || nxState == 26809 || nxState == 26810) : !isOpaqueState(nxState) {
                            let aoB0: Float = isWater ? 1.0 : (isOpaqueBlock(wx: wx - 1, wy: wy - 1, wz: wz) ? 0.78 : 1.0)
                            appendQuad(
                                opaque: &opaque, water: &water, isWater: isWater,
                                p0: SIMD3<Float>(fx, fy, fz + 1),
                                p1: SIMD3<Float>(fx, topY, fz + 1),
                                p2: SIMD3<Float>(fx, topY, fz),
                                p3: SIMD3<Float>(fx, fy, fz),
                                ao0: aoB0, ao1: 1.0, ao2: 1.0, ao3: aoB0,
                                color: SIMD4<Float>(sideRGB * 0.68, alpha),
                                extra: SIMD4<Float>(topRGB * 0.68, sideFlag)
                            )
                        }

                        // +Z face (south, 78%)
                        let pzState = blockState(wx: wx, wy: wy, wz: wz + 1)
                        if isWater ? (pzState == 0 || pzState == 26809 || pzState == 26810) : !isOpaqueState(pzState) {
                            let aoB0: Float = isWater ? 1.0 : (isOpaqueBlock(wx: wx, wy: wy - 1, wz: wz + 1) ? 0.78 : 1.0)
                            appendQuad(
                                opaque: &opaque, water: &water, isWater: isWater,
                                p0: SIMD3<Float>(fx + 1, fy, fz + 1),
                                p1: SIMD3<Float>(fx + 1, topY, fz + 1),
                                p2: SIMD3<Float>(fx, topY, fz + 1),
                                p3: SIMD3<Float>(fx, fy, fz + 1),
                                ao0: aoB0, ao1: 1.0, ao2: 1.0, ao3: aoB0,
                                color: SIMD4<Float>(sideRGB * 0.78, alpha),
                                extra: SIMD4<Float>(topRGB * 0.78, sideFlag)
                            )
                        }

                        // -Z face (north, 64%)
                        let nzState = blockState(wx: wx, wy: wy, wz: wz - 1)
                        if isWater ? (nzState == 0 || nzState == 26809 || nzState == 26810) : !isOpaqueState(nzState) {
                            let aoB0: Float = isWater ? 1.0 : (isOpaqueBlock(wx: wx, wy: wy - 1, wz: wz - 1) ? 0.78 : 1.0)
                            appendQuad(
                                opaque: &opaque, water: &water, isWater: isWater,
                                p0: SIMD3<Float>(fx, fy, fz),
                                p1: SIMD3<Float>(fx, topY, fz),
                                p2: SIMD3<Float>(fx + 1, topY, fz),
                                p3: SIMD3<Float>(fx + 1, fy, fz),
                                ao0: aoB0, ao1: 1.0, ao2: 1.0, ao3: aoB0,
                                color: SIMD4<Float>(sideRGB * 0.64, alpha),
                                extra: SIMD4<Float>(topRGB * 0.64, sideFlag)
                            )
                        }
                    }
                }
            }
        }

        return ChunkMeshData(
            coord: coord,
            opaqueVertices: opaque,
            waterVertices: water,
            isExplored: true
        )
    }

    private static func meshPredictedChunk(
        coord: ChunkCoord,
        gen: SeedBiomeGenerator,
        dimension: Dimension,
        maxY: Int
    ) -> ChunkMeshData {
        let step = 2
        let cells = 16 / step // 8x8 cells per chunk
        let baseWX = coord.cx * 16
        let baseWZ = coord.cz * 16
        let stepF = Float(step)

        var opaque: [VoxelVertex] = []
        var water: [VoxelVertex] = []
        opaque.reserveCapacity(cells * cells * 18)

        for gz in 0..<cells {
            let wzInt = baseWZ + gz * step
            let wz = Float(wzInt)
            for gx in 0..<cells {
                let wxInt = baseWX + gx * step
                let wx = Float(wxInt)
                let h = min(gen.predictedHeight(atBlockX: wxInt, z: wzInt, dimension: dimension), maxY)
                if dimension == .end && h == 0 { continue }

                let b = gen.biome(atBlockX: wxInt, z: wzInt, dimension: dimension)
                let (r, g, bCol) = gen.elevationTintedColor(biome: b, elevation: Double(h), dimension: dimension)
                let jitter = blockJitter(wx: wxInt, wy: h, wz: wzInt)
                let topRGB = SIMD3<Float>(Float(r) / 255.0 * jitter, Float(g) / 255.0 * jitter, Float(bCol) / 255.0 * jitter)
                let sideRGB = SIMD3<Float>(0.50 * jitter, 0.38 * jitter, 0.27 * jitter)
                let isWater = (dimension == .overworld && h <= 62)
                let topY = Float(h) + (isWater ? 0.88 : 1.0)
                let baseY = Float(max(dimension == .overworld ? -64 : 0, h - 12))
                let alpha: Float = isWater ? 0.62 : 0.85
                let flag: Float = isWater ? 2.0 : 0.0

                appendQuad(
                    opaque: &opaque, water: &water, isWater: isWater,
                    p0: SIMD3<Float>(wx, topY, wz),
                    p1: SIMD3<Float>(wx, topY, wz + stepF),
                    p2: SIMD3<Float>(wx + stepF, topY, wz + stepF),
                    p3: SIMD3<Float>(wx + stepF, topY, wz),
                    ao0: 1, ao1: 1, ao2: 1, ao3: 1,
                    color: SIMD4<Float>(topRGB, alpha),
                    extra: SIMD4<Float>(topRGB, flag)
                )

                let hPX = min(gen.predictedHeight(atBlockX: wxInt + step, z: wzInt, dimension: dimension), maxY)
                if hPX < h {
                    let dropY = max(baseY, Float(hPX))
                    appendQuad(
                        opaque: &opaque, water: &water, isWater: isWater,
                        p0: SIMD3<Float>(wx + stepF, dropY, wz),
                        p1: SIMD3<Float>(wx + stepF, topY, wz),
                        p2: SIMD3<Float>(wx + stepF, topY, wz + stepF),
                        p3: SIMD3<Float>(wx + stepF, dropY, wz + stepF),
                        ao0: 0.84, ao1: 1, ao2: 1, ao3: 0.84,
                        color: SIMD4<Float>((isWater ? topRGB : sideRGB) * 0.82, alpha),
                        extra: SIMD4<Float>(topRGB * 0.82, isWater ? 2.0 : 1.0)
                    )
                }
                let hNX = min(gen.predictedHeight(atBlockX: wxInt - step, z: wzInt, dimension: dimension), maxY)
                if hNX < h {
                    let dropY = max(baseY, Float(hNX))
                    appendQuad(
                        opaque: &opaque, water: &water, isWater: isWater,
                        p0: SIMD3<Float>(wx, dropY, wz + stepF),
                        p1: SIMD3<Float>(wx, topY, wz + stepF),
                        p2: SIMD3<Float>(wx, topY, wz),
                        p3: SIMD3<Float>(wx, dropY, wz),
                        ao0: 0.84, ao1: 1, ao2: 1, ao3: 0.84,
                        color: SIMD4<Float>((isWater ? topRGB : sideRGB) * 0.68, alpha),
                        extra: SIMD4<Float>(topRGB * 0.68, isWater ? 2.0 : 1.0)
                    )
                }
                let hPZ = min(gen.predictedHeight(atBlockX: wxInt, z: wzInt + step, dimension: dimension), maxY)
                if hPZ < h {
                    let dropY = max(baseY, Float(hPZ))
                    appendQuad(
                        opaque: &opaque, water: &water, isWater: isWater,
                        p0: SIMD3<Float>(wx + stepF, dropY, wz + stepF),
                        p1: SIMD3<Float>(wx + stepF, topY, wz + stepF),
                        p2: SIMD3<Float>(wx, topY, wz + stepF),
                        p3: SIMD3<Float>(wx, dropY, wz + stepF),
                        ao0: 0.84, ao1: 1, ao2: 1, ao3: 0.84,
                        color: SIMD4<Float>((isWater ? topRGB : sideRGB) * 0.78, alpha),
                        extra: SIMD4<Float>(topRGB * 0.78, isWater ? 2.0 : 1.0)
                    )
                }
                let hNZ = min(gen.predictedHeight(atBlockX: wxInt, z: wzInt - step, dimension: dimension), maxY)
                if hNZ < h {
                    let dropY = max(baseY, Float(hNZ))
                    appendQuad(
                        opaque: &opaque, water: &water, isWater: isWater,
                        p0: SIMD3<Float>(wx, dropY, wz),
                        p1: SIMD3<Float>(wx, topY, wz),
                        p2: SIMD3<Float>(wx + stepF, topY, wz),
                        p3: SIMD3<Float>(wx + stepF, dropY, wz),
                        ao0: 0.84, ao1: 1, ao2: 1, ao3: 0.84,
                        color: SIMD4<Float>((isWater ? topRGB : sideRGB) * 0.64, alpha),
                        extra: SIMD4<Float>(topRGB * 0.64, isWater ? 2.0 : 1.0)
                    )
                }
            }
        }

        return ChunkMeshData(
            coord: coord,
            opaqueVertices: opaque,
            waterVertices: water,
            isExplored: false
        )
    }

    @inline(__always)
    private static func isOpaqueState(_ sid: UInt16) -> Bool {
        if sid == 0 || sid == 26809 || sid == 26810 { return false }
        let kind = BlockPalette.appearance(forStateID: sid).kind
        return kind == .solid
    }

    @inline(__always)
    private static func blockJitter(wx: Int, wy: Int, wz: Int) -> Float {
        var h = UInt32(bitPattern: Int32(truncatingIfNeeded: wx)) &* 374761393
        h &+= UInt32(bitPattern: Int32(truncatingIfNeeded: wy)) &* 668265263
        h &+= UInt32(bitPattern: Int32(truncatingIfNeeded: wz)) &* 2147483647
        h = (h ^ (h >> 13)) &* 1274126177
        let n = Float(h & 0xFF) / 255.0
        return 0.96 + n * 0.08
    }

    @inline(__always)
    private static func appendQuad(
        opaque: inout [VoxelVertex],
        water: inout [VoxelVertex],
        isWater: Bool,
        p0: SIMD3<Float>,
        p1: SIMD3<Float>,
        p2: SIMD3<Float>,
        p3: SIMD3<Float>,
        ao0: Float,
        ao1: Float,
        ao2: Float,
        ao3: Float,
        color: SIMD4<Float>,
        extra: SIMD4<Float>
    ) {
        let v0 = VoxelVertex(position: p0, color: color, topTintAndFlag: extra, faceUV: SIMD2<Float>(0, 0), ao: ao0)
        let v1 = VoxelVertex(position: p1, color: color, topTintAndFlag: extra, faceUV: SIMD2<Float>(0, 1), ao: ao1)
        let v2 = VoxelVertex(position: p2, color: color, topTintAndFlag: extra, faceUV: SIMD2<Float>(1, 1), ao: ao2)
        let v3 = VoxelVertex(position: p3, color: color, topTintAndFlag: extra, faceUV: SIMD2<Float>(1, 0), ao: ao3)

        if isWater {
            if ao0 + ao2 > ao1 + ao3 {
                water.append(v0); water.append(v1); water.append(v2)
                water.append(v0); water.append(v2); water.append(v3)
            } else {
                water.append(v1); water.append(v2); water.append(v3)
                water.append(v1); water.append(v3); water.append(v0)
            }
        } else {
            if ao0 + ao2 > ao1 + ao3 {
                opaque.append(v0); opaque.append(v1); opaque.append(v2)
                opaque.append(v0); opaque.append(v2); opaque.append(v3)
            } else {
                opaque.append(v1); opaque.append(v2); opaque.append(v3)
                opaque.append(v1); opaque.append(v3); opaque.append(v0)
            }
        }
    }
}
