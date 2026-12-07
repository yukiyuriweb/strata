import Foundation
import XCTest
@testable import Strata

final class AnvilParserTests: XCTestCase {
    func testParsesRegionFileName() {
        XCTAssertEqual(RegionCoord.parse(fileName: "r.0.-1.mca"), RegionCoord(rx: 0, rz: -1))
        XCTAssertEqual(RegionCoord.parse(fileName: "r.-12.34.mca"), RegionCoord(rx: -12, rz: 34))
        XCTAssertNil(RegionCoord.parse(fileName: "level.dat"))
        XCTAssertNil(RegionCoord.parse(fileName: "r.0.mca"))
    }

    func testParsesZlibCompressedNBTPayload() throws {
        var nbt = Data()
        // Root TAG_Compound ""
        nbt.append(10)
        nbt.appendBigEndian(UInt16(0))
        // TAG_Long "seed" = 1234567890123456789
        nbt.append(4)
        nbt.appendNBTString("seed")
        nbt.appendBigEndian(Int64(1_234_567_890_123_456_789))
        // TAG_End
        nbt.append(0)

        let compressed = try ZlibCodec.compressZlib(nbt)
        let parsed = try NBTParser.parse(compressed)
        XCTAssertEqual(parsed["seed"]?.int64Value, 1_234_567_890_123_456_789)
    }

    func testParsesSyntheticAnvilRegionAndRendersImage() throws {
        // Build a synthetic chunk at local (0, 0) with section Y = 4 (world Y = 64..79):
        // palette: [0: minecraft:air, 1: minecraft:grass_block, 2: minecraft:water]
        // At ly = 2 (world Y = 66): (lx=0, lz=0) = grass_block (1), (lx=1, lz=0) = water (2), rest air (0)
        // At ly = 0 (world Y = 64): all stone/grass via palette index 1
        var longs = [Int64](repeating: 0, count: 256) // 4096 blocks / 16 entries per 64-bit long = 256 longs
        func setBlock(lx: Int, ly: Int, lz: Int, paletteIndex: UInt64) {
            let blockIndex = (ly << 8) | (lz << 4) | lx
            let longIndex = blockIndex / 16
            let bitOffset = (blockIndex % 16) * 4
            var word = UInt64(bitPattern: longs[longIndex])
            word &= ~(0xF << bitOffset)
            word |= (paletteIndex & 0xF) << bitOffset
            longs[longIndex] = Int64(bitPattern: word)
        }

        for lz in 0..<16 {
            for lx in 0..<16 {
                setBlock(lx: lx, ly: 0, lz: lz, paletteIndex: 1)
            }
        }
        setBlock(lx: 0, ly: 2, lz: 0, paletteIndex: 1) // grass at Y = 66
        setBlock(lx: 1, ly: 2, lz: 0, paletteIndex: 2) // water at Y = 66

        var chunkNBT = Data()
        chunkNBT.append(10) // Root compound ""
        chunkNBT.appendBigEndian(UInt16(0))

        // TAG_List "sections" of TAG_Compound, length 1
        chunkNBT.append(9)
        chunkNBT.appendNBTString("sections")
        chunkNBT.append(10)
        chunkNBT.appendBigEndian(Int32(1))

        // Section compound
        chunkNBT.append(1) // TAG_Byte "Y" = 4
        chunkNBT.appendNBTString("Y")
        chunkNBT.append(4)

        chunkNBT.append(10) // TAG_Compound "block_states"
        chunkNBT.appendNBTString("block_states")

        // TAG_List "palette" of TAG_Compound, length 3
        chunkNBT.append(9)
        chunkNBT.appendNBTString("palette")
        chunkNBT.append(10)
        chunkNBT.appendBigEndian(Int32(3))
        for name in ["minecraft:air", "minecraft:grass_block", "minecraft:water"] {
            chunkNBT.append(8)
            chunkNBT.appendNBTString("Name")
            chunkNBT.appendNBTString(name)
            chunkNBT.append(0)
        }

        // TAG_Long_Array "data"
        chunkNBT.append(12)
        chunkNBT.appendNBTString("data")
        chunkNBT.appendBigEndian(Int32(longs.count))
        for val in longs {
            chunkNBT.appendBigEndian(val)
        }

        chunkNBT.append(0) // end block_states
        chunkNBT.append(0) // end section
        chunkNBT.append(0) // end root

        let compressedChunk = try ZlibCodec.compressZlib(chunkNBT)

        // Assemble minimal 3-sector MCA file (2 header sectors + 1 chunk sector)
        var mca = Data(repeating: 0, count: 4096 * 3)
        // Chunk (0, 0) located at sector 2, count 1
        mca[0] = 0
        mca[1] = 0
        mca[2] = 2
        mca[3] = 1

        let chunkLen = UInt32(compressedChunk.count + 1)
        let offset = 4096 * 2
        mca[offset] = UInt8((chunkLen >> 24) & 0xFF)
        mca[offset + 1] = UInt8((chunkLen >> 16) & 0xFF)
        mca[offset + 2] = UInt8((chunkLen >> 8) & 0xFF)
        mca[offset + 3] = UInt8(chunkLen & 0xFF)
        mca[offset + 4] = 2 // Zlib
        mca.replaceSubrange((offset + 5)..<(offset + 5 + compressedChunk.count), with: compressedChunk)

        let surface = try XCTUnwrap(
            AnvilParser.parseRegionData(mca, coord: RegionCoord(rx: 0, rz: 0), modifiedAt: Date())
        )
        XCTAssertEqual(surface.chunkCount, 1)
        XCTAssertEqual(surface.heights[0], 66) // (0, 0) grass
        XCTAssertEqual(surface.heights[1], 66) // (1, 0) water
        XCTAssertEqual(surface.heights[2], 64) // (2, 0) base grass
        XCTAssertEqual(surface.colors[0], BlockPalette.appearance(for: "minecraft:grass_block").packedRGBA)
        XCTAssertEqual(surface.colors[1], BlockPalette.appearance(for: "minecraft:water").packedRGBA)

        let image = try XCTUnwrap(surface.renderCGImage())
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 512)
    }
}

private extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var big = value.bigEndian
        Swift.withUnsafeBytes(of: &big) { append(contentsOf: $0) }
    }

    mutating func appendNBTString(_ string: String) {
        let utf8 = Array(string.utf8)
        appendBigEndian(UInt16(utf8.count))
        append(contentsOf: utf8)
    }
}
