import Foundation
import XCTest
@testable import Strata

final class PumpVoxelTests: XCTestCase {
    func testParsesPumpRegionFilename() {
        XCTAssertEqual(RegionCoord.parse(fileName: "r.1.-1.pump"), RegionCoord(rx: 1, rz: -1))
        XCTAssertEqual(RegionCoord.parse(fileName: "r.0.0.pump"), RegionCoord(rx: 0, rz: 0))
    }

    func testVoxelVertexStrideMatchesMetalLayout() {
        XCTAssertEqual(MemoryLayout<VoxelVertex>.stride, 64)
    }

    func testParsesLocalPumpkinWorldIfPresent() throws {
        let regionDir = URL(fileURLWithPath: "/Users/yuki/foundry/pumpkin-server/JOIN THIS WORLD/dimensions/minecraft/overworld/region")
        let pumpFile = regionDir.appendingPathComponent("r.0.0.pump")
        guard FileManager.default.fileExists(atPath: pumpFile.path), ZstdCodec.isAvailable else {
            return
        }

        let surface = try XCTUnwrap(
            PumpParser.parseRegionSurface(url: pumpFile, coord: RegionCoord(rx: 0, rz: 0), modifiedAt: Date())
        )
        XCTAssertGreaterThan(surface.chunkCount, 0)
        XCTAssertNotNil(surface.renderCGImage())

        let mesh = VoxelMeshBuilder.buildMesh(
            regionDirectory: regionDir,
            cameraX: 760,
            cameraZ: -260,
            maxY: 320,
            dimension: .overworld,
            seed: nil,
            chunkRadius: 2
        )
        XCTAssertGreaterThan(mesh.chunkCount, 0)
        XCTAssertGreaterThan(mesh.opaqueVertices.count, 1000)
    }
}
