import SwiftUI
import SwiftData

@main
struct PuroApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(AppEnvironment.container)
    }
}
