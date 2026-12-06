import Foundation
import Testing

@testable import ChartKit

@Suite("Chart snapshot")
struct ChartSnapshotTests {
    @Test func `it round-trips as readable JSON`() throws {
        let snapshot = ChartSnapshot(
            engine: "vela", engineVersion: "0.11.1",
            document: .object(["workspace": .object(["layout": .string("1")])]))
        let data = try JSONEncoder().encode(snapshot)
        #expect(String(decoding: data, as: UTF8.self).contains(#""layout":"1""#))
        #expect(try JSONDecoder().decode(ChartSnapshot.self, from: data) == snapshot)
    }

    @Test func `a new snapshot has the current format`() {
        let snapshot = ChartSnapshot(engine: "vela", engineVersion: "1", document: .null)
        #expect(snapshot.format == ChartSnapshot.currentFormat)
    }

    @Test func `a format below one is rejected when decoding`() {
        let json = #"{"format":0,"engine":"vela","engineVersion":"1","document":null}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ChartSnapshot.self, from: Data(json.utf8))
        }
    }

    @Test func `JSON values round-trip with sorted keys`() throws {
        let value = JSONValue.object([
            "b": .array([.number(1.5), .bool(true), .null]), "a": .string("x"),
        ])
        #expect(String(decoding: value.jsonData, as: UTF8.self) == #"{"a":"x","b":[1.5,true,null]}"#)
        #expect(try JSONValue(jsonData: value.jsonData) == value)
    }
}
