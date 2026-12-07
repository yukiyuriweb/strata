import Foundation
import XCTest
@testable import Strata

final class LiveStateTests: XCTestCase {
    func testDecodesSpecPayload() throws {
        let json = """
        {
          "updated_at": 1733572000,
          "world_path": "/Users/yuki/foundry/pumpkin-server/world",
          "seed": 1234567890123456789,
          "players": [
            {
              "uuid": "550e8400-e29b-41d4-a716-446655440000",
              "name": "Player1",
              "dimension": "overworld",
              "x": 124.5,
              "y": 64.0,
              "z": -310.2,
              "yaw": 135.0
            }
          ]
        }
        """

        let state = try JSONDecoder().decode(LiveState.self, from: Data(json.utf8))
        XCTAssertEqual(state.updatedAt, 1_733_572_000)
        XCTAssertEqual(state.worldPath, "/Users/yuki/foundry/pumpkin-server/world")
        XCTAssertEqual(state.seed, 1_234_567_890_123_456_789)
        XCTAssertEqual(state.players.count, 1)

        let player = try XCTUnwrap(state.players.first)
        XCTAssertEqual(player.uuid, "550e8400-e29b-41d4-a716-446655440000")
        XCTAssertEqual(player.name, "Player1")
        XCTAssertEqual(player.dimension, .overworld)
        XCTAssertEqual(player.x, 124.5, accuracy: 0.0001)
        XCTAssertEqual(player.y, 64.0, accuracy: 0.0001)
        XCTAssertEqual(player.z, -310.2, accuracy: 0.0001)
        XCTAssertEqual(player.yaw, 135.0, accuracy: 0.0001)
    }

    func testDecodesNamespacedDimensions() throws {
        let json = """
        {
          "updated_at": 1733572001,
          "world_path": "/tmp/world",
          "seed": -42,
          "players": [
            {
              "uuid": "a",
              "name": "NetherWalker",
              "dimension": "minecraft:the_nether",
              "x": 0,
              "y": 64,
              "z": 0,
              "yaw": 0
            },
            {
              "uuid": "b",
              "name": "EndWalker",
              "dimension": "minecraft:the_end",
              "x": 10,
              "y": 70,
              "z": -5,
              "yaw": 180
            }
          ]
        }
        """

        let state = try JSONDecoder().decode(LiveState.self, from: Data(json.utf8))
        XCTAssertEqual(state.seed, -42)
        XCTAssertEqual(state.players.map(\.dimension), [.nether, .end])
    }
}
