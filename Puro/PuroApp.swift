import SwiftUI
import SwiftData

@main
struct PuroApp: App {
    var body: some Scene {
        WindowGroup {
            LedgerWindow()
        }
    }
}

private struct LedgerWindow: View {
    @Environment(\.scenePhase) private var phase
    @State private var ready = false

    var body: some View {
        Group {
            if ready {
                ContentView().modelContainer(AppEnvironment.container)
            } else {
                Color.appBackground.ignoresSafeArea()
            }
        }
        .onChange(of: phase, initial: true) { _, newPhase in
            guard newPhase == .active, !ready else { return }
            AppEnvironment.startForegroundLedger()
            ready = true
        }
    }
}
