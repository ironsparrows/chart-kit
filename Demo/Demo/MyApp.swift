import SwiftUI

@main struct MyApp: App {
    /// Built once for the app's life; a view's `init` runs on every parent update.
    @State private var controller = DemoChart.makeController()

    var body: some Scene {
        WindowGroup {
            ContentView(controller: controller)
        }
    }
}
