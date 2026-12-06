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
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = NSBitmapImageRep(cgImage: item.image).representation(using: .png, properties: [:])
        try? data?.write(to: url)
        #endif
    }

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
