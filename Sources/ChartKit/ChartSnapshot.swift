import Foundation

/// A chart's saved state: market, series style, indicators, drawings and layout, as its engine describes them. The
/// visible range is not restored; a restored chart opens on its newest bars.
///
/// A snapshot encodes as readable JSON. Only the engine that produced it can restore it.
public struct ChartSnapshot: Codable, Sendable, Equatable {
    /// The snapshot format this version writes.
    public static let currentFormat = 1

    /// The format the snapshot was written in.
    public let format: Int
    /// The name of the engine that produced the snapshot.
    public let engine: String
    /// The version of that engine.
    public let engineVersion: String
    let document: JSONValue

    init(engine: String, engineVersion: String, document: JSONValue) {
        format = Self.currentFormat
        self.engine = engine
        self.engineVersion = engineVersion
        self.document = document
    }

    /// Decodes a snapshot, rejecting a format below 1.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        format = try container.decode(Int.self, forKey: .format)
        guard format >= 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .format, in: container, debugDescription: "Snapshot format \(format) is not valid.")
        }
        engine = try container.decode(String.self, forKey: .engine)
        engineVersion = try container.decode(String.self, forKey: .engineVersion)
        document = try container.decode(JSONValue.self, forKey: .document)
    }
}
