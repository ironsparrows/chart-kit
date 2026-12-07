import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
import UniformTypeIdentifiers
#endif

/// The system's way to hand a chart image to the user.
@MainActor
enum ChartShare {
    /// Shows the share sheet on iOS. On macOS, opens a save panel, attached to the key window when there is one, and
    /// shows an alert when the image cannot be written.
    static func present(_ item: ChartShareItem) {
        #if canImport(UIKit)
        guard let top = topViewController() else { return }
        let sheet = UIActivityViewController(activityItems: [UIImage(cgImage: item.image)], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(
            x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        top.present(sheet, animated: true)
        #elseif canImport(AppKit)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = item.suggestedName + ".png"
        let image = item.image
        let window = NSApp.keyWindow
        let save: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try write(image, to: url)
            } catch {
                let alert = NSAlert(error: error)
                if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: save) } else { panel.begin(completionHandler: save) }
        #endif
    }

    #if canImport(AppKit) && !canImport(UIKit)
    /// Writes `image` as a PNG file at `url`.
    static func write(_ image: CGImage, to url: URL) throws {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
    }
    #endif

    #if canImport(UIKit)
    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
    #endif
}
