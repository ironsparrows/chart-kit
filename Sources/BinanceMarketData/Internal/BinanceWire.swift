import ChartKitCore
import Foundation

// MARK: - Intervals

/// The kline intervals Binance serves and how a requested timeframe maps onto them.
struct BinanceInterval: Equatable {
    let code: String
    let timeframe: Timeframe

    static let native: [BinanceInterval] = [
        BinanceInterval(code: "1m", timeframe: .minutes(1)),
        BinanceInterval(code: "3m", timeframe: .minutes(3)),
        BinanceInterval(code: "5m", timeframe: .minutes(5)),
        BinanceInterval(code: "15m", timeframe: .minutes(15)),
        BinanceInterval(code: "30m", timeframe: .minutes(30)),
        BinanceInterval(code: "1h", timeframe: .hours(1)),
        BinanceInterval(code: "2h", timeframe: .hours(2)),
        BinanceInterval(code: "4h", timeframe: .hours(4)),
        BinanceInterval(code: "6h", timeframe: .hours(6)),
        BinanceInterval(code: "8h", timeframe: .hours(8)),
        BinanceInterval(code: "12h", timeframe: .hours(12)),
        BinanceInterval(code: "1d", timeframe: .days(1)),
        BinanceInterval(code: "3d", timeframe: .days(3)),
        BinanceInterval(code: "1w", timeframe: .weeks(1)),
        BinanceInterval(code: "1M", timeframe: .months(1)),
    ]

    /// The largest native interval whose span divides `timeframe`, or `nil` below one minute.
    static func best(for timeframe: Timeframe) -> BinanceInterval? {
        if let exact = native.first(where: { $0.timeframe == timeframe }) { return exact }
        let target = timeframe.duration
        return native.last { interval in
            let span = interval.timeframe.duration
            return span <= target && target.components.seconds % span.components.seconds == 0
        }
    }

    /// How many native bars make one bar of `timeframe`.
    func ratio(to timeframe: Timeframe) -> Int {
        Int(timeframe.duration.components.seconds / self.timeframe.duration.components.seconds)
    }
}

// MARK: - Wire

/// One kline row: `[openTime, open, high, low, close, volume, closeTime, …]`.
struct BinanceKline: Decodable {
    let bar: Bar

    init(from decoder: any Decoder) throws {
        var row = try decoder.unkeyedContainer()
        let openTime = try row.decode(Int64.self)
        var numbers: [Double] = []
        for _ in 0..<5 {
            let text = try row.decode(String.self)
            guard let number = Double(text) else {
                throw DecodingError.dataCorruptedError(in: row, debugDescription: "Not a number: \(text)")
            }
            numbers.append(number)
        }
        bar = Bar(
            time: Date(timeIntervalSince1970: Double(openTime) / 1_000),
            open: numbers[0], high: numbers[1], low: numbers[2], close: numbers[3], volume: numbers[4])
    }
}

/// A `kline` stream message.
struct BinanceKlineEvent: Decodable {
    let bar: Bar

    private struct Payload: Decodable {
        let t: Int64
        let o: String
        let h: String
        let l: String
        let c: String
        let v: String
    }

    private enum CodingKeys: String, CodingKey {
        case e, k
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(String.self, forKey: .e) == "kline" else {
            throw DecodingError.dataCorruptedError(forKey: .e, in: container, debugDescription: "Not a kline event.")
        }
        let k = try container.decode(Payload.self, forKey: .k)
        guard let open = Double(k.o), let high = Double(k.h), let low = Double(k.l), let close = Double(k.c),
            let volume = Double(k.v)
        else {
            throw DecodingError.dataCorruptedError(forKey: .k, in: container, debugDescription: "Not a number.")
        }
        bar = Bar(
            time: Date(timeIntervalSince1970: Double(k.t) / 1_000),
            open: open, high: high, low: low, close: close, volume: volume)
    }
}

/// The `exchangeInfo` answer, reduced to what symbol search needs.
struct BinanceExchangeInfo: Decodable {
    let symbols: [Entry]

    struct Entry: Decodable {
        let symbol: String
        let status: String
        let baseAsset: String
        let quoteAsset: String
        let filters: [Filter]

        var tickSize: Double? {
            filters.first { $0.filterType == "PRICE_FILTER" }?.tickSize.flatMap(Double.init)
        }
    }

    struct Filter: Decodable {
        let filterType: String
        let tickSize: String?
    }
}
