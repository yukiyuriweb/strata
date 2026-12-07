import CoreGraphics
import Foundation

public struct RegionCoord: Hashable, Sendable, Comparable {
    public let rx: Int
    public let rz: Int

    public init(rx: Int, rz: Int) {
        self.rx = rx
        self.rz = rz
    }

    public static func < (lhs: RegionCoord, rhs: RegionCoord) -> Bool {
        if lhs.rx != rhs.rx { return lhs.rx < rhs.rx }
        return lhs.rz < rhs.rz
    }

    /// Parses filenames like `r.0.-1.mca` or `r.0.-1.pump`.
    public static func parse(fileName: String) -> RegionCoord? {
        guard fileName.hasPrefix("r."),
              fileName.hasSuffix(".mca") || fileName.hasSuffix(".pump")
        else { return nil }
        let parts = fileName.split(separator: ".")
        guard parts.count == 4, let rx = Int(parts[1]), let rz = Int(parts[2]) else { return nil }
        return RegionCoord(rx: rx, rz: rz)
    }
}

public struct RegionSurface: Sendable {
    public static let size = 512

    public let coord: RegionCoord
    public let modifiedAt: Date
    public let heights: [Int16]
    public let colors: [UInt32]
    public let chunkCount: Int

    public init(
        coord: RegionCoord,
        modifiedAt: Date,
        heights: [Int16],
        colors: [UInt32],
        chunkCount: Int
    ) {
        self.coord = coord
        self.modifiedAt = modifiedAt
        self.heights = heights
        self.colors = colors
        self.chunkCount = chunkCount
    }

    /// Renders a 512x512 RGBA8 top-down CGImage with northwest heightmap shading.
    public func renderCGImage() -> CGImage? {
        let dim = Self.size
        var pixels = [UInt8](repeating: 0, count: dim * dim * 4)

        for z in 0..<dim {
            let rowBase = z * dim
            for x in 0..<dim {
                let idx = rowBase + x
                let packed = colors[idx]
                if packed == 0 { continue }

                let h = heights[idx]
                var shade: Double = 1.0
                if h != Int16.min {
                    let hNorth = z > 0 ? heights[idx - dim] : h
                    let hWest = x > 0 ? heights[idx - 1] : h
                    var diff = 0
                    if hNorth != Int16.min { diff += Int(h) - Int(hNorth) }
                    if hWest != Int16.min { diff += Int(h) - Int(hWest) }
                    let clamped = max(-4, min(4, diff))
                    shade = 1.0 + Double(clamped) * 0.055
                }

                let r = min(255.0, max(0.0, Double((packed >> 24) & 0xFF) * shade))
                let g = min(255.0, max(0.0, Double((packed >> 16) & 0xFF) * shade))
                let b = min(255.0, max(0.0, Double((packed >> 8) & 0xFF) * shade))

                let out = idx * 4
                pixels[out] = UInt8(r)
                pixels[out + 1] = UInt8(g)
                pixels[out + 2] = UInt8(b)
                pixels[out + 3] = 255
            }
        }

        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }

        return CGImage(
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: dim * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

public enum AnvilParser {
    private static let sectorBytes = 4096

    public static func parseRegion(url: URL, coord: RegionCoord, modifiedAt: Date, maxY: Int = 320) -> RegionSurface? {
        guard let fileData = try? Data(contentsOf: url, options: .mappedIfSafe),
              fileData.count >= sectorBytes * 2
        else { return nil }

        return parseRegionData(fileData, coord: coord, modifiedAt: modifiedAt, maxY: maxY)
    }

    public static func parseRegionData(_ data: Data, coord: RegionCoord, modifiedAt: Date, maxY: Int = 320) -> RegionSurface? {
        guard data.count >= sectorBytes * 2 else { return nil }

        let total = RegionSurface.size * RegionSurface.size
        var heights = [Int16](repeating: Int16.min, count: total)
        var colors = [UInt32](repeating: 0, count: total)
        var chunkCount = 0

        data.withUnsafeBytes { rawBuf in
            let bytes = rawBuf.bindMemory(to: UInt8.self)
            for chunkIndex in 0..<1024 {
                let headerPos = chunkIndex * 4
                let sectorOffset = (Int(bytes[headerPos]) << 16)
                    | (Int(bytes[headerPos + 1]) << 8)
                    | Int(bytes[headerPos + 2])
                let sectorCount = Int(bytes[headerPos + 3])
                if sectorOffset == 0 || sectorCount == 0 { continue }

                let byteOffset = sectorOffset * sectorBytes
                guard byteOffset + 5 <= bytes.count else { continue }

                let length = (Int(bytes[byteOffset]) << 24)
                    | (Int(bytes[byteOffset + 1]) << 16)
                    | (Int(bytes[byteOffset + 2]) << 8)
                    | Int(bytes[byteOffset + 3])
                let compressionType = bytes[byteOffset + 4]
                guard length > 1, byteOffset + 4 + length <= bytes.count else { continue }

                let payloadSlice = data.subdata(in: (byteOffset + 5)..<(byteOffset + 4 + length))
                let chunkData: Data
                switch compressionType {
                case 1, 2: // GZip or Zlib
                    guard let inflated = try? ZlibCodec.decompress(payloadSlice) else { continue }
                    chunkData = inflated
                case 3: // Uncompressed
                    chunkData = payloadSlice
                default:
                    continue
                }

                guard let root = try? NBTParser.parse(chunkData) else { continue }
                let localChunkX = chunkIndex & 31
                let localChunkZ = chunkIndex >> 5
                if extractChunkSurface(
                    root: root,
                    chunkOriginX: localChunkX * 16,
                    chunkOriginZ: localChunkZ * 16,
                    maxY: maxY,
                    heights: &heights,
                    colors: &colors
                ) {
                    chunkCount += 1
                }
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

    private static func extractChunkSurface(
        root: NBTTag,
        chunkOriginX: Int,
        chunkOriginZ: Int,
        maxY: Int,
        heights: inout [Int16],
        colors: inout [UInt32]
    ) -> Bool {
        // Support both 1.18+ (`sections`) and legacy (`Level.Sections`)
        let sectionTags = root["sections"]?.listValue ?? root["Level"]?["Sections"]?.listValue
        guard let sectionTags, !sectionTags.isEmpty else { return false }

        struct ParsedSection {
            let sectionY: Int
            let palette: [BlockAppearance]
            let data: [Int64]?
        }

        var sections: [ParsedSection] = []
        sections.reserveCapacity(sectionTags.count)

        for tag in sectionTags {
            guard let sy = tag["Y"]?.int32Value else { continue }
            guard let blockStates = tag["block_states"],
                  let paletteList = blockStates["palette"]?.listValue,
                  !paletteList.isEmpty
            else { continue }

            var palette: [BlockAppearance] = []
            palette.reserveCapacity(paletteList.count)
            var hasVisible = false
            for entry in paletteList {
                let name = entry["Name"]?.stringValue ?? "minecraft:air"
                let appearance = BlockPalette.appearance(for: name)
                if appearance.isVisibleSurface { hasVisible = true }
                palette.append(appearance)
            }
            if !hasVisible { continue }

            sections.append(ParsedSection(
                sectionY: Int(sy),
                palette: palette,
                data: blockStates["data"]?.longArrayValue
            ))
        }

        guard !sections.isEmpty else { return false }
        sections.sort { $0.sectionY > $1.sectionY }

        var filled = 0
        var columnFilled = [Bool](repeating: false, count: 256)

        for section in sections {
            if filled == 256 { break }
            let baseY = section.sectionY * 16
            if baseY > maxY { continue }
            let topLocalY = min(15, maxY - baseY)
            if topLocalY < 0 { continue }

            if section.palette.count == 1 {
                let app = section.palette[0]
                guard app.isVisibleSurface else { continue }
                let topY = Int16(baseY + topLocalY)
                let packed = app.packedRGBA
                for lz in 0..<16 {
                    let rz = chunkOriginZ + lz
                    for lx in 0..<16 {
                        let col = (lz << 4) | lx
                        if columnFilled[col] { continue }
                        columnFilled[col] = true
                        filled += 1
                        let idx = rz * RegionSurface.size + (chunkOriginX + lx)
                        heights[idx] = topY
                        colors[idx] = packed
                    }
                }
                continue
            }

            guard let dataLongs = section.data, !dataLongs.isEmpty else { continue }
            let bitsPerEntry = max(4, Int(ceil(log2(Double(section.palette.count)))))
            let entriesPerLong = 64 / bitsPerEntry
            let mask: UInt64 = (1 << bitsPerEntry) - 1

            for ly in stride(from: topLocalY, through: 0, by: -1) {
                if filled == 256 { break }
                let yOffset = ly << 8
                let worldY = Int16(baseY + ly)
                for lz in 0..<16 {
                    let zOffset = yOffset | (lz << 4)
                    let rz = chunkOriginZ + lz
                    for lx in 0..<16 {
                        let col = (lz << 4) | lx
                        if columnFilled[col] { continue }

                        let blockIndex = zOffset | lx
                        let longIndex = blockIndex / entriesPerLong
                        guard longIndex < dataLongs.count else { continue }
                        let bitOffset = (blockIndex % entriesPerLong) * bitsPerEntry
                        let rawWord = UInt64(bitPattern: dataLongs[longIndex])
                        let paletteIdx = Int((rawWord >> bitOffset) & mask)
                        guard paletteIdx < section.palette.count else { continue }

                        let app = section.palette[paletteIdx]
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
}
