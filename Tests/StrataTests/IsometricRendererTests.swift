import CoreGraphics
import Foundation
import XCTest
@testable import Strata

final class IsometricRendererTests: XCTestCase {
    func testRotationAndUnrotationRoundTrip() {
        let dx = 42.5
        let dz = -19.25
        for rot in IsometricRotation.allCases {
            let (rx, rz) = rot.rotate(dx: dx, dz: dz)
            let (ux, uz) = rot.unrotate(rx: rx, rz: rz)
            XCTAssertEqual(ux, dx, accuracy: 0.0001)
            XCTAssertEqual(uz, dz, accuracy: 0.0001)
        }
    }

    func testProjectionAndInverseDeltaMatchFormula() {
        let proj = IsometricProjection(
            cameraX: 100,
            cameraZ: -50,
            baseY: 64,
            zoom: 2.0,
            rotation: .northEast,
            viewportSize: CGSize(width: 800, height: 600)
        )

        let p0 = proj.project(x: 100, y: 64, z: -50)
        XCTAssertEqual(p0.x, 400, accuracy: 0.0001)
        XCTAssertEqual(p0.y, 300, accuracy: 0.0001)

        // Higher Y should move upwards (smaller screenY)
        let pHigh = proj.project(x: 100, y: 84, z: -50)
        XCTAssertEqual(pHigh.x, 400, accuracy: 0.0001)
        XCTAssertLessThan(pHigh.y, p0.y)

        // Moving (dx, dz) on ground plane and inverting screen delta should recover (dx, dz)
        let pMoved = proj.project(x: 112, y: 64, z: -43)
        let (dx, dz) = proj.screenDeltaToWorld(dsx: pMoved.x - p0.x, dsy: pMoved.y - p0.y)
        XCTAssertEqual(dx, 12.0, accuracy: 0.0001)
        XCTAssertEqual(dz, 7.0, accuracy: 0.0001)
    }

    func testRendersIsometricImageWithAndWithoutYSlice() throws {
        let inputFull = IsometricRenderer.RenderInput(
            viewportSize: CGSize(width: 320, height: 240),
            cameraX: 0,
            cameraZ: 0,
            zoom: 2.0,
            rotation: .southEast,
            maxY: 320,
            dimension: .overworld,
            seed: 1_234_567_890_123_456_789,
            regions: [:]
        )
        let fullImage = try XCTUnwrap(IsometricRenderer.render(input: inputFull))
        XCTAssertEqual(fullImage.width, 320)
        XCTAssertEqual(fullImage.height, 240)

        let inputSliced = IsometricRenderer.RenderInput(
            viewportSize: CGSize(width: 320, height: 240),
            cameraX: 0,
            cameraZ: 0,
            zoom: 2.0,
            rotation: .northWest,
            maxY: 40,
            dimension: .overworld,
            seed: 1_234_567_890_123_456_789,
            regions: [:]
        )
        let slicedImage = try XCTUnwrap(IsometricRenderer.render(input: inputSliced))
        XCTAssertEqual(slicedImage.width, 320)
        XCTAssertEqual(slicedImage.height, 240)
    }
}
