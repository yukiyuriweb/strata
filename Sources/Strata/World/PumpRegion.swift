import Foundation

/// Parsed 3D voxel chunk (16x16 horizontal, vertical sections from `minY`).
/// Stores dense `UInt16` global block state IDs per section for fast 3D meshing and Y-slicing.
public struct VoxelChunk: Sendable {
    public let chunkX: Int
    public let chunkZ: Int
    public let minY: Int
    public let sectionCount: Int
    /// Each entry is either empty (homogeneous air) or 4096 `UInt16` state IDs in Y->Z->X order.
    public let sections: [[UInt16]]

    public init(chunkX: Int, chunkZ: Int, minY: Int, sections: [[UInt16]]) {
        self.chunkX = chunkX
        self.chunkZ = chunkZ
        self.minY = minY
        self.sectionCount = sections.count
        self.sections = sections
    }

    @inline(__always)
    public func stateID(lx: Int, worldY: Int, lz: Int) -> UInt16 {
        let relY = worldY - minY
        guard relY >= 0 else { return 0 }
        let secIdx = relY >> 4
        guard secIdx < sectionCount else { return 0 }
        let sec = sections[secIdx]
        if sec.isEmpty { return 0 }
        let ly = relY & 15
        return sec[(ly << 8) | (lz << 4) | lx]
    }
}

/// Native parser for PumpkinMC `.pump` v1 region containers and `PCHK` v1 chunk payloads.
public enum PumpParser {
    private static let sectorSize = 256
    private static let headerBytes = 33 * 256 // 0x2100

    public static func parseRegionSurface(
        url: URL,
        coord: RegionCoord,
        modifiedAt: Date,
        maxY: Int = 320
    ) -> RegionSurface? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count >= headerBytes
        else { return nil }

        return parseRegionSurfaceData(data, coord: coord, modifiedAt: modifiedAt, maxY: maxY)
    }

    public static func parseRegionSurfaceData(
        _ data: Data,
        coord: RegionCoord,
        modifiedAt: Date,
        maxY: Int = 320
    ) -> RegionSurface? {
        guard data.count >= headerBytes else { return nil }
        guard data[0] == 0x50, data[1] == 0x55, data[2] == 0x4D, data[3] == 0x50 else { return nil }

        let total = RegionSurface.size * RegionSurface.size
        var heights = [Int16](repeating: Int16.min, count: total)
        var colors = [UInt32](repeating: 0, count: total)
        var chunkCount = 0

        for chunkIndex in 0..<1024 {
            let entryPos = 256 + chunkIndex * 8
            let sectorOffset = Int(readUInt32BE(data, at: entryPos))
            let byteLength = Int(readUInt32BE(data, at: entryPos + 4))
            if sectorOffset == 0 || byteLength <= 12 { continue }

            let frameStart = sectorOffset * sectorSize
            guard frameStart + byteLength <= data.count else { continue }
            let uncompressedLen = Int(readUInt32BE(data, at: frameStart))
            guard uncompressedLen > 31, uncompressedLen <= 64 * 1024 * 1024 else { continue }

            let compressed = data.subdata(in: (frameStart + 12)..<(frameStart + byteLength))
            guard let raw = try? ZstdCodec.decompress(compressed, expectedSize: uncompressedLen) else {
                continue
            }

            let localChunkX = chunkIndex & 31
            let localChunkZ = chunkIndex >> 5
            if extractPCHKSurface(
                raw: raw,
                chunkOriginX: localChunkX * 16,
                chunkOriginZ: localChunkZ * 16,
                maxY: maxY,
                heights: &heights,
                colors: &colors
            ) {
                chunkCount += 1
            }
        }

        return RegionSurface(
            coord: coord,
            modifiedAt: modifiedAt,
            heights: heights,
            colors: colors,
            chunkCount: chunkCount
        )
    }

    /// Loads 3D `VoxelChunk`s around `(centerChunkX, centerChunkZ)` within `chunkRadius` from `.pump` files in `regionDirectory`.
    public static func loadVoxelChunks(
        regionDirectory: URL,
        centerChunkX: Int,
        centerChunkZ: Int,
        chunkRadius: Int
    ) -> [ChunkCoord: VoxelChunk] {
        var coords: [ChunkCoord] = []
        coords.reserveCapacity((chunkRadius * 2 + 1) * (chunkRadius * 2 + 1))
        for dz in -chunkRadius...chunkRadius {
            for dx in -chunkRadius...chunkRadius {
                coords.append(ChunkCoord(cx: centerChunkX + dx, cz: centerChunkZ + dz))
            }
        }
        return loadSpecificVoxelChunks(regionDirectory: regionDirectory, coords: coords)
    }

    /// Loads only the specified `coords` from `.pump` files in `regionDirectory`, grouped by region file.
    public static func loadSpecificVoxelChunks(
        regionDirectory: URL,
        coords: [ChunkCoord]
    ) -> [ChunkCoord: VoxelChunk] {
        var neededByRegion: [RegionCoord: [(localIdx: Int, cx: Int, cz: Int)]] = [:]
        for c in coords {
            let rx = c.cx >= 0 ? (c.cx >> 5) : ((c.cx + 1) / 32 - 1)
            let rz = c.cz >= 0 ? (c.cz >> 5) : ((c.cz + 1) / 32 - 1)
            let lx = c.cx & 31
            let lz = c.cz & 31
            let idx = (lz << 5) | lx
            neededByRegion[RegionCoord(rx: rx, rz: rz), default: []].append((idx, c.cx, c.cz))
        }

        var result: [ChunkCoord: VoxelChunk] = [:]
        for (regCoord, targets) in neededByRegion {
            let url = regionDirectory.appendingPathComponent("r.\(regCoord.rx).\(regCoord.rz).pump")
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.count >= headerBytes,
                  data[0] == 0x50, data[1] == 0x55, data[2] == 0x4D, data[3] == 0x50
            else { continue }

            for target in targets {
                let entryPos = 256 + target.localIdx * 8
                let sectorOffset = Int(readUInt32BE(data, at: entryPos))
                let byteLength = Int(readUInt32BE(data, at: entryPos + 4))
                if sectorOffset == 0 || byteLength <= 12 { continue }

                let frameStart = sectorOffset * sectorSize
                guard frameStart + byteLength <= data.count else { continue }
                let uncompressedLen = Int(readUInt32BE(data, at: frameStart))
                guard uncompressedLen > 31, uncompressedLen <= 64 * 1024 * 1024 else { continue }

                let compressed = data.subdata(in: (frameStart + 12)..<(frameStart + byteLength))
                guard let raw = try? ZstdCodec.decompress(compressed, expectedSize: uncompressedLen),
                      let chunk = parsePCHKChunk(raw: raw)
                else { continue }

                result[ChunkCoord(cx: target.cx, cz: target.cz)] = chunk
            }
        }
        return result
    }

    public static func parsePCHKChunk(raw: Data) -> VoxelChunk? {
        guard raw.count >= 33 else { return nil }
        guard raw[0] == 0x50, raw[1] == 0x43, raw[2] == 0x48, raw[3] == 0x4B, raw[4] == 1 else {
            return nil
        }

        let cx = Int(readInt32BE(raw, at: 9))
        let cz = Int(readInt32BE(raw, at: 13))
        let minYRaw = Int(readInt32BE(raw, at: 17))
        // Pumpkin writes min_y in blocks (e.g. -64) or section index (-4); normalize to block Y.
        let minY = abs(minYRaw) <= 24 && minYRaw != 0 ? (minYRaw * 16) : minYRaw
        let flags = raw[22]

        var off = 31
        for bit: UInt8 in [0x02, 0x04, 0x08] where (flags & bit) != 0 {
            off += 37 * 8
        }
        guard off + 2 <= raw.count else { return nil }
        let sectionCount = Int(readUInt16BE(raw, at: off))
        off += 2

        var sections: [[UInt16]] = []
        sections.reserveCapacity(sectionCount)

        for _ in 0..<sectionCount {
            guard off < raw.count else { return nil }
            let bmode = raw[off]
            off += 1

            switch bmode {
            case 0:
                guard off + 2 <= raw.count else { return nil }
                let sid = readUInt16BE(raw, at: off)
                off += 2
                if sid == 0 || sid == 26809 || sid == 26810 {
                    sections.append([])
                } else {
                    sections.append([UInt16](repeating: sid, count: 4096))
                }
            case 1:
                guard off + 2 <= raw.count else { return nil }
                let plen = Int(readUInt16BE(raw, at: off))
                off += 2
                guard off + plen * 4 + 4096 <= raw.count else { return nil }
                var palette = [UInt16](repeating: 0, count: plen)
                var hasNonAir = false
                for p in 0..<plen {
                    let sid = readUInt16BE(raw, at: off + p * 4)
                    palette[p] = sid
                    if sid != 0 && sid != 26809 && sid != 26810 { hasNonAir = true }
                }
                off += plen * 4
                if !hasNonAir {
                    sections.append([])
                } else {
                    var blocks = [UInt16](repeating: 0, count: 4096)
                    for k in 0..<4096 {
                        let idx = Int(raw[off + k])
                        if idx < plen {
                            blocks[k] = palette[idx]
                        }
                    }
                    sections.append(blocks)
                }
                off += 4096
            case 2:
                guard off + 8192 <= raw.count else { return nil }
                var blocks = [UInt16](repeating: 0, count: 4096)
                for k in 0..<4096 {
                    blocks[k] = readUInt16BE(raw, at: off + k * 2)
                }
                sections.append(blocks)
                off += 8192
            default:
                return nil
            }

            // Skip biome section
            guard off < raw.count else { return nil }
            let imode = raw[off]
            off += 1
            if imode == 0 {
                off += 1
            } else if imode == 1 {
                guard off < raw.count else { return nil }
                let plen = Int(raw[off])
                off += 1 + plen * 3 + 64
            } else {
                return nil
            }

            // Skip lighting nibbles
            guard off < raw.count else { return nil }
            let lflags = raw[off]
            off += 1
            if (lflags & 0x01) != 0 { off += 2048 }
            if (lflags & 0x02) != 0 { off += 2048 }
        }

        return VoxelChunk(chunkX: cx, chunkZ: cz, minY: minY, sections: sections)
    }

    private static func extractPCHKSurface(
        raw: Data,
        chunkOriginX: Int,
        chunkOriginZ: Int,
        maxY: Int,
        heights: inout [Int16],
        colors: inout [UInt32]
    ) -> Bool {
        guard let chunk = parsePCHKChunk(raw: raw) else { return false }

        var filled = 0
        var columnFilled = [Bool](repeating: false, count: 256)

        for sIdx in stride(from: chunk.sectionCount - 1, through: 0, by: -1) {
            if filled == 256 { break }
            let sec = chunk.sections[sIdx]
            if sec.isEmpty { continue }

            let baseY = chunk.minY + sIdx * 16
            if baseY > maxY { continue }
            let topLocalY = min(15, maxY - baseY)
            if topLocalY < 0 { continue }

            for ly in stride(from: topLocalY, through: 0, by: -1) {
                if filled == 256 { break }
                let yOff = ly << 8
                let worldY = Int16(baseY + ly)
                for lz in 0..<16 {
                    let zOff = yOff | (lz << 4)
                    let rz = chunkOriginZ + lz
                    for lx in 0..<16 {
                        let col = (lz << 4) | lx
                        if columnFilled[col] { continue }
                        let sid = sec[zOff | lx]
                        if sid == 0 || sid == 26809 || sid == 26810 { continue }

                        let app = BlockPalette.appearance(forStateID: sid)
                        if app.isVisibleSurface {
                            columnFilled[col] = true
                            filled += 1
                            let idx = rz * RegionSurface.size + (chunkOriginX + lx)
                            heights[idx] = worldY
                            colors[idx] = app.packedRGBA
                        }
                    }
                }
            }
        }

        return filled > 0
    }

    @inline(__always)
    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    @inline(__always)
    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    @inline(__always)
    private static func readInt32BE(_ data: Data, at offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32BE(data, at: offset))
    }
}

public struct ChunkCoord: Hashable, Sendable {
    public let cx: Int
    public let cz: Int

    public init(cx: Int, cz: Int) {
        self.cx = cx
        self.cz = cz
    }
}
