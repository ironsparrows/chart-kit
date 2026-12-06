import ChartKit
import ChartKitCore
import Foundation
import Testing

@testable import ChartKit

private struct Boom: Error {}

extension ChartControllerTests {
    @Suite("Events") @MainActor struct Events {
        @Test func `a crosshair event reaches the crosshair stream`() async {
            let (controller, engine) = await ChartControllerTests.started()
            var moves = controller.crosshairMoves().makeAsyncIterator()
            let crosshair = Crosshair(
                time: Date(timeIntervalSince1970: 60), price: 101.5, pane: .price,
                bar: Bar(time: Date(timeIntervalSince1970: 60), open: 1, high: 2, low: 0.5, close: 1.5),
                values: ["sma": 99])
            engine.emit(.crosshair(crosshair))
            engine.emit(.crosshair(nil))
            #expect(await moves.next() == .some(crosshair))
            #expect(await moves.next() == .some(nil))
        }

        @Test func `a tap event reaches the tap stream`() async {
            let (controller, engine) = await ChartControllerTests.started()
            var taps = controller.taps().makeAsyncIterator()
            let tap = ChartTap(time: Date(timeIntervalSince1970: 5), price: 3, pane: .price)
            engine.emit(.tap(tap))
            #expect(await taps.next() == tap)
        }

        @Test func `a data source failure reaches the error stream with its message`() async {
            let (controller, engine) = await ChartControllerTests.started()
            var errors = controller.dataSourceErrors().makeAsyncIterator()
            engine.emit(
                .dataSourceFailed(
                    DataSourceFailure(
                        source: "BINANCE", symbol: "BINANCE:BTCUSDT", timeframe: .oneHour, error: Boom())))
            let failure = await errors.next()
            #expect(failure?.source == "BINANCE")
            #expect(failure?.symbol == "BINANCE:BTCUSDT")
            #expect(failure?.timeframe == .oneHour)
            #expect(failure?.error is Boom)
            #expect(failure?.message == Boom().localizedDescription)
        }

        @Test func `every subscriber sees the same event`() async {
            let (controller, engine) = await ChartControllerTests.started()
            var first = controller.taps().makeAsyncIterator()
            var second = controller.taps().makeAsyncIterator()
            let tap = ChartTap(time: nil, price: nil, pane: nil)
            engine.emit(.tap(tap))
            #expect(await first.next() == tap)
            #expect(await second.next() == tap)
        }

        @Test func `the streams finish when the controller is released`() async {
            var controller: ChartController? = ChartController(
                engine: RecordingEngine(), symbol: "BINANCE:BTCUSDT", timeframe: .oneHour)
            let stream = controller!.taps()
            controller = nil
            var iterator = stream.makeAsyncIterator()
            #expect(await iterator.next() == nil)
        }
    }
}
