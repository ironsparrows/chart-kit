import Foundation
import Testing

@testable import ChartKitCore

@Suite("Timeframe coding")
struct TimeframeCodingTests {
    @Test func `it round-trips through JSON`() throws {
        let timeframe = Timeframe.minutes(15)
        let decoded = try JSONDecoder().decode(Timeframe.self, from: JSONEncoder().encode(timeframe))
        #expect(decoded == timeframe)
    }

    @Test(arguments: [#"{"value":0,"unit":"minute"}"#, #"{"value":-3,"unit":"minute"}"#, #"{"value":1,"unit":"fortnight"}"#])
    func `invalid payloads throw`(json: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Timeframe.self, from: Data(json.utf8))
        }
    }

    @Test func `a unit encodes as its bare name`() throws {
        let data = try JSONEncoder().encode(["u": Timeframe.Unit.minute])
        #expect(String(decoding: data, as: UTF8.self) == #"{"u":"minute"}"#)
    }
}
