import SwiftUI

@main
struct DynamicPeninsula26App: App {
    @StateObject private var model = PeninsulaModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
        }
    }
}
