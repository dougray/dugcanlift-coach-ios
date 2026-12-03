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
        }
        .coachModelContainer()
        .commands { CoachCommands() }
    }
}

private extension Scene {
    /// The store. A debug build launched with `-coachUITestSample` gets the
    /// in-memory sample instead (`UITestSample`); a release build has no such
    /// path at all.
    func coachModelContainer() -> some Scene {
        #if DEBUG
        return modelContainer(UITestSample.isOn ? UITestSample.shared : UITestSample.live)
        #else
        return modelContainer(for: CoachSchema.models)
        #endif
    }
}
