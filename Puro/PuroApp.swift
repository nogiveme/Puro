import SwiftUI
import SwiftData
import Combine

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
            guard newPhase == .active else { return }
            if ready {
                AppEnvironment.refreshLedgerDay()
            } else {
                AppEnvironment.startForegroundLedger()
                ready = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if ready && phase == .active { AppEnvironment.refreshLedgerDay() }
        }
    }
}
