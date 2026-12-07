import Foundation
import XCTest
@testable import Strata

final class StructureLocatorTests: XCTestCase {
    func testCompassDirections() {
        XCTAssertEqual(CompassDirection.from(dx: 0, dz: -100), .north)
        XCTAssertEqual(CompassDirection.from(dx: 100, dz: -100), .northEast)
        XCTAssertEqual(CompassDirection.from(dx: 100, dz: 0), .east)
        XCTAssertEqual(CompassDirection.from(dx: 100, dz: 100), .southEast)
        XCTAssertEqual(CompassDirection.from(dx: 0, dz: 100), .south)
        XCTAssertEqual(CompassDirection.from(dx: -100, dz: 100), .southWest)
        XCTAssertEqual(CompassDirection.from(dx: -100, dz: 0), .west)
        XCTAssertEqual(CompassDirection.from(dx: -100, dz: -100), .northWest)
    }

    func testFindsOverworldAndNetherStructuresDeterministically() {
        let seed: Int64 = 1_234_567_890_123_456_789
        let all = Set(StructureCategory.allCases)

        let overworld1 = StructureLocator.nearestStructures(
            seed: seed,
            dimension: .overworld,
            originX: 0,
            originZ: 0,
            enabledCategories: all
        )
        let overworld2 = StructureLocator.nearestStructures(
            seed: seed,
            dimension: .overworld,
            originX: 0,
            originZ: 0,
            enabledCategories: all
        )
        XCTAssertEqual(overworld1, overworld2)
        XCTAssertEqual(overworld1.count, StructureCategory.categories(for: .overworld).count)
        for i in 1..<overworld1.count {
            XCTAssertLessThanOrEqual(overworld1[i - 1].distance, overworld1[i].distance)
        }

        let nether = StructureLocator.nearestStructures(
            seed: seed,
            dimension: .nether,
            originX: 120,
            originZ: -80,
            enabledCategories: all
        )
        XCTAssertEqual(nether.count, 2)
        XCTAssertEqual(Set(nether.map(\.category)), [.netherFortress, .bastionRemnant])
    }

    func testBiomeTileRenders128x128Image() throws {
        let gen = SeedBiomeGenerator(seed: 42)
        let img = try XCTUnwrap(gen.renderBiomeTile(coord: RegionCoord(rx: 0, rz: 0), dimension: .overworld))
        XCTAssertEqual(img.width, 128)
        XCTAssertEqual(img.height, 128)
    }
}
