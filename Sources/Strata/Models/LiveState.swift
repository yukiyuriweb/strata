import Foundation

public enum Dimension: String, Codable, Hashable, CaseIterable, Sendable {
    case overworld
    case nether
    case end

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self).lowercased()
        switch raw {
        case "overworld", "minecraft:overworld":
            self = .overworld
        case "nether", "the_nether", "minecraft:the_nether":
            self = .nether
        case "end", "the_end", "minecraft:the_end":
            self = .end
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown dimension: \(raw)"
            )
        }
    }
}

public struct PlayerState: Codable, Identifiable, Hashable, Sendable {
    public let uuid: String
    public let name: String
    public let dimension: Dimension
    public let x: Double
    public let y: Double
    public let z: Double
    public let yaw: Double

    public var id: String { uuid }

    public init(
        uuid: String,
        name: String,
        dimension: Dimension,
        x: Double,
        y: Double,
        z: Double,
        yaw: Double
    ) {
        self.uuid = uuid
        self.name = name
        self.dimension = dimension
        self.x = x
        self.y = y
        self.z = z
        self.yaw = yaw
    }
}

public struct LiveState: Codable, Equatable, Sendable {
    public static let defaultFilePath = "/tmp/pumpkin_live_state.json"

    public let updatedAt: Int64
    public let worldPath: String
    public let seed: Int64
    public let players: [PlayerState]

    enum CodingKeys: String, CodingKey {
        case updatedAt = "updated_at"
        case worldPath = "world_path"
        case seed
        case players
    }

    public init(updatedAt: Int64, worldPath: String, seed: Int64, players: [PlayerState]) {
        self.updatedAt = updatedAt
        self.worldPath = worldPath
        self.seed = seed
        self.players = players
    }

    public static func load(from url: URL = URL(fileURLWithPath: defaultFilePath)) throws -> LiveState {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(LiveState.self, from: data)
    }
}
