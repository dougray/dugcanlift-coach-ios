import SwiftUI
import SwiftData
import LiftCore
import LiftMap

@main
struct CoachApp: App {
    init() {
        // The second lock on MapLibre: nothing it asks for ever leaves the
        // device. The street download is the kit's own, not MapLibre's.
        MapNetworkGuard.install()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .uiTestSampleStore()
        }
        .modelContainer(for: CoachSchema.models)
        .commands { CoachCommands() }
    }
}

private extension View {
    /// A debug build launched with `-coachUITestSample` reads the in-memory
    /// sample (`UITestSample`), set on the view so it overrides the scene's
    /// store for everything below it. Without the argument, and in every
    /// release build, the view is unchanged and the scene's store is the one.
    @ViewBuilder
    func uiTestSampleStore() -> some View {
        #if DEBUG
        if UITestSample.isOn {
            modelContainer(UITestSample.shared)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
