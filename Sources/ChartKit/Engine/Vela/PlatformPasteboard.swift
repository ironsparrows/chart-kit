import Foundation
#if canImport(UIKit)
import UIKit
import UniformTypeIdentifiers
typealias PlatformPasteboard = UIPasteboard
#elseif canImport(AppKit)
import AppKit
typealias PlatformPasteboard = NSPasteboard
#endif

/// The pasteboard type that marks drawings a chart copied.
private let chartDrawingsType = "dev.chartkit.drawings"

extension PlatformPasteboard {
    /// The drawings a chart copied, as the text it wrote them in, or `nil` when the pasteboard holds none.
    ///
    /// Reading first checks for the chart's own pasteboard type, which shows no paste prompt, and reads nothing
    /// else, so text copied elsewhere never reaches the chart. Setting it replaces the pasteboard's contents with the
    /// text, both as plain text and under that type.
    var chartDrawings: String? {
        get {
            #if canImport(UIKit)
            guard contains(pasteboardTypes: [chartDrawingsType]),
                  let data = data(forPasteboardType: chartDrawingsType)
            else { return nil }
            return String(decoding: data, as: UTF8.self)
            #else
            let type = NSPasteboard.PasteboardType(chartDrawingsType)
            guard availableType(from: [type]) != nil else { return nil }
            return string(forType: type)
            #endif
        }
        set {
            #if canImport(UIKit)
            items = newValue.map { [[UTType.plainText.identifier: $0, chartDrawingsType: Data($0.utf8)]] } ?? []
            #else
            clearContents()
            guard let newValue else { return }
            setString(newValue, forType: .string)
            setString(newValue, forType: NSPasteboard.PasteboardType(chartDrawingsType))
            #endif
        }
    }
}
