import ChartKit
import Foundation
import SwiftUI
import Testing

// The code samples of README.md and the DocC articles, copied verbatim, so they keep compiling against the public API.
// Samples that need a running chart are only type-checked.

// MARK: - Quick start

struct MarketApp: App {
    @State private var chart = ChartController(
        dataSource: ExchangeSource(),
        symbol: "EXCHANGE:BTCUSD",
        timeframe: .oneHour,
        configuration: ChartConfiguration(
            initialIndicators: [.volume, .rsi(length: 14)],
            stateStore: .file(at: .applicationSupportDirectory.appending(path: "chart.json"))
        )
    )

    var body: some Scene {
        WindowGroup {
            ChartView(chart)
        }
    }
}

// MARK: - A data source

/// Candles from an HTTP API that answers rows of `[time in ms, open, high, low, close, volume]`, oldest first.
struct ExchangeSource: MarketDataSource {
    let name = "EXCHANGE"
    var session = URLSession.shared

    func bars(for request: BarRequest) async throws -> [Bar] {
        var query = [
            URLQueryItem(name: "symbol", value: request.symbol.ticker),
            URLQueryItem(name: "seconds", value: "\(request.timeframe.duration.components.seconds)"),
            URLQueryItem(name: "limit", value: "\(request.range.limit ?? 500)"),
        ]
        if let end = request.range.to {
            query.append(URLQueryItem(name: "end", value: "\(Int(end.timeIntervalSince1970 * 1_000))"))
        }
        let url = URL(string: "https://api.example.com/candles")!.appending(queryItems: query)
        let (data, _) = try await session.data(from: url)
        return try JSONDecoder().decode([[Double]].self, from: data).map(Self.bar)
    }

    static func bar(_ row: [Double]) throws -> Bar {
        guard row.count == 6 else { throw URLError(.cannotParseResponse) }
        return Bar(time: Date(timeIntervalSince1970: row[0] / 1_000),
                   open: row[1], high: row[2], low: row[3], close: row[4], volume: row[5])
    }
}

// MARK: - Live bars

extension ExchangeSource {
    func liveBars(for symbol: Symbol, timeframe: Timeframe) -> AsyncThrowingStream<Bar, any Error> {
        var url = URL(string: "wss://api.example.com/candles")!
        url.append(queryItems: [
            URLQueryItem(name: "symbol", value: symbol.ticker),
            URLQueryItem(name: "seconds", value: "\(timeframe.duration.components.seconds)"),
        ])
        let socket = session.webSocketTask(with: url)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    while true {
                        guard case .string(let text) = try await socket.receive() else { continue }
                        continuation.yield(try Self.bar(JSONDecoder().decode([Double].self, from: Data(text.utf8))))
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                socket.cancel(with: .goingAway, reason: nil)
            }
            socket.resume()
        }
    }
}

// MARK: - Bindings

struct TimeframePicker: View {
    @Bindable var chart: ChartController

    var body: some View {
        Picker("Timeframe", selection: $chart.timeframe) {
            Text("1h").tag(Timeframe.oneHour)
            Text("4h").tag(Timeframe.fourHours)
            Text("1D").tag(Timeframe.oneDay)
        }
    }
}

// MARK: - A state store

/// Keeps the snapshot in memory, which suits previews and tests.
actor MemoryStateStore: ChartStateStore {
    private var snapshot: ChartSnapshot?
    private var backup: ChartSnapshot?

    func load() async throws -> ChartSnapshot? { snapshot }
    func save(_ snapshot: ChartSnapshot) async throws { self.snapshot = snapshot }
    func backUp() async throws { backup = snapshot }
}

@Suite("Documentation samples")
@MainActor struct DocumentationSamplesTests {
    @Test func `the quick start builds its app`() {
        _ = MarketApp()
    }

    @Test func `the data source sample reads the newest bars`() async throws {
        let ticker = UUID().uuidString
        let url = URL(string: "https://api.example.com/candles?symbol=\(ticker)&seconds=3600&limit=2")!
        StubURLProtocol.stub(url, with: .init(contentType: "application/json", body: Data(Self.twoRows.utf8)))
        let source = ExchangeSource(session: StubURLProtocol.session())

        let bars = try await source.bars(
            for: BarRequest(symbol: Symbol(ticker, source: "EXCHANGE"), timeframe: .oneHour, range: .init(limit: 2)))

        #expect(bars == [
            Bar(time: Date(timeIntervalSince1970: 1_700_000_000), open: 1, high: 2, low: 0.5, close: 1.5, volume: 10),
            Bar(time: Date(timeIntervalSince1970: 1_700_003_600), open: 1.5, high: 2.5, low: 1, close: 2, volume: 20),
        ])
    }

    @Test func `the data source sample pages back from the request's end`() async throws {
        let ticker = UUID().uuidString
        let url = URL(
            string: "https://api.example.com/candles?symbol=\(ticker)&seconds=900&limit=500&end=1700007200000")!
        StubURLProtocol.stub(url, with: .init(contentType: "application/json", body: Data(Self.twoRows.utf8)))
        let source = ExchangeSource(session: StubURLProtocol.session())

        let bars = try await source.bars(
            for: BarRequest(
                symbol: Symbol(ticker), timeframe: .fifteenMinutes,
                range: .init(to: Date(timeIntervalSince1970: 1_700_007_200))))

        #expect(bars.count == 2)
        #expect(StubURLProtocol.requests(to: url) == 1)
    }

    @Test func `the data source sample rejects a row without six values`() async throws {
        let ticker = UUID().uuidString
        let url = URL(string: "https://api.example.com/candles?symbol=\(ticker)&seconds=3600&limit=500")!
        StubURLProtocol.stub(url, with: .init(contentType: "application/json", body: Data("[[1700000000000,1,2,0.5]]".utf8)))
        let source = ExchangeSource(session: StubURLProtocol.session())

        await #expect(throws: URLError(.cannotParseResponse)) {
            try await source.bars(for: BarRequest(symbol: Symbol(ticker), timeframe: .oneHour))
        }
    }

    @Test func `the data source sample needs only a name and bars`() async throws {
        let source = ExchangeSource()
        #expect(source.displayName == "EXCHANGE")
        #expect(try await source.symbols().isEmpty)
    }

    @Test func `the binding sample builds a picker over the chart`() {
        _ = TimeframePicker(chart: ChartController(dataSource: ExchangeSource(), symbol: "BTCUSD", timeframe: .oneHour))
    }

    @Test func `the state store sample keeps the chart in a file`() {
        let configuration = ChartConfiguration(
            initialIndicators: [.volume],
            stateStore: .file(at: .applicationSupportDirectory.appending(path: "Charts/main.json"))
        )

        #expect(configuration.stateStore is FileChartStateStore)
        #expect(configuration.initialIndicators == [.volume])
    }

    @Test func `the memory store sample returns the snapshot it saved`() async throws {
        let snapshot = try JSONDecoder().decode(
            ChartSnapshot.self,
            from: Data(#"{"format":1,"engine":"vela","engineVersion":"0.11.1","document":{}}"#.utf8))
        let store = MemoryStateStore()
        #expect(try await store.load() == nil)

        try await store.save(snapshot)

        #expect(try await store.load() == snapshot)
    }

    @Test func `the snapshot sample needs a started chart`() async {
        let chart = ChartController(dataSource: ExchangeSource(), symbol: "EXCHANGE:BTCUSD", timeframe: .oneHour)
        await #expect {
            try await Self.saveAndRestore(chart)
        } throws: { error in
            (error as? ChartError)?.code == .notStarted
        }
    }

    // MARK: - Samples that need a running chart

    private static func saveAndRestore(_ chart: ChartController) async throws {
        let snapshot = try await chart.snapshot()
        let data = try JSONEncoder().encode(snapshot)

        // Later, on this chart or another one:
        try await chart.restore(JSONDecoder().decode(ChartSnapshot.self, from: data))
    }

    private static func drive(_ chart: ChartController) async throws {
        chart.symbol = "EXCHANGE:ETHUSD"
        chart.seriesStyle = .heikinAshi
        try await chart.viewport.show(.oneWeek)
    }

    private static func addIndicators(to chart: ChartController) async throws {
        let rsi = try await chart.indicators.add(.rsi(length: 14))
        try await chart.indicators.update(rsi, inputs: ["length": .int(21)])
        try await chart.indicators.move(rsi, to: .newPane)

        let catalog = try await chart.indicators.catalog()
        if let supertrend = catalog.first(where: { $0.kind == "supertrend" }) {
            try await chart.indicators.add(.named(supertrend.kind, inputs: ["mult": .double(2.5)]))
        }
    }

    private static func addDrawings(to chart: ChartController) async throws {
        // Arm a tool: the user's next taps on the chart place the drawing.
        try await chart.drawings.begin(.trendLine)

        // Or place a drawing from Swift.
        let level = try await chart.drawings.add(.horizontalLine, at: [ChartPoint(time: .now, price: 64_000)])
        try await chart.drawings.setLocked(level, true)
    }

    private static func reportFailures(of chart: ChartController) async {
        for await failure in chart.dataSourceErrors() {
            print("\(failure.source) failed on \(failure.symbol): \(failure.message)")
        }
    }

    private static let twoRows = "[[1700000000000,1,2,0.5,1.5,10],[1700003600000,1.5,2.5,1,2,20]]"
}
