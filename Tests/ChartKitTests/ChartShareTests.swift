#if os(macOS)
import CoreGraphics
import Foundation
import Testing

@testable import ChartKit

@Suite("Chart share")
@MainActor struct ChartShareTests {
    @Test func `a chart image is written as a PNG and a failed write throws`() throws {
        let image = try #require(
            CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage())
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let url = folder.appending(path: "chart.png")
        try ChartShare.write(image, to: url)
        let header = try Data(contentsOf: url).prefix(8)
        #expect(header == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        #expect(throws: (any Error).self) {
            try ChartShare.write(image, to: folder.appending(path: "missing/folder/chart.png"))
        }
    }
}
#endif
